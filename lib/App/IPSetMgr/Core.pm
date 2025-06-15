#!/usr/bin/perl
#################################################################
#################################################################

use strict;


#################################################################
#################################################################
##
## class for process
##
#################################################################
#################################################################

package App::IPSetMgr::Core;

$App::IPSetMgr::Core::VERSION = '1.0';

use Getopt::Object;
use base qw(Getopt::Object);

use Class::Accessorize::Common;
use Proc::Simple::Loop;
use File::DirScan;

use App::IPSetMgr::Util::Timer;
use App::IPSetMgr::Util::IP;

use App::IPSetMgr::Set;
use App::IPSetMgr::Apply;
use App::IPSetMgr::Apply::IPSet;
use App::IPSetMgr::Source;

use Module::Pluggable
    search_path => 'App::IPSetMgr::Commands',
    sub_name => '_subcmds',
    except => ['App::IPSetMgr::Commands::base',
                'App::IPSetMgr::Commands::base_fileload' ],
    #instantiate => 'new',
    require => 1,
    inner => 0,
    ;

use Module::Pluggable
    search_path => 'App::IPSetMgr::Input',
    sub_name => '_inpmods',
    except => ['App::IPSetMgr::Input::base'],
    require => 1,
    inner => 0,
    ;

use Pod::Usage;

use Devel::StackTrace;

use JSON;

use DBI;

use File::Basename;
use File::Watch;

use Time::HiRes qw( gettimeofday tv_interval );

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $new = new App::IPSetMgr::Util::Timer( 'ipsetmgr' );

    my $self = $class->SUPER::new(

            'help|?'            => 0,
            'man'               => 0,
            'verbose|v'         => 0,
            'debug'             => 0,
            'version'           => 0,
	    'timings'		=> 0,

            'database=s'        => '/var/lib/ipsetmgr/ipset.db',
            'init|initalise'    => 0,

            # All use requires a sub-command
            'command|cmd|c=s'   => undef,

            # For commands that could support a file
            'filename|file|f=s' => undef,

            'format=s'          => 'ipset',

            'force'             => 0,

            # For commands that add/del
            # should result be applied immediately
            'apply'             => 0,

            # commands that deal with block/unblock
            # should check this for mode
            'remove'            => 0,

            # To define entries in a db queue entity
            'setname=s'         => undef,

            'comment=s'         => '',
            'source=s'          => '',

            'handler=s'         => undef,
            'name=s'            => undef,

            'params=s'          => undef,

            'poll_period|poll-period=i'        => 5,

        );
    $self->AddValues( {
        # replaced with one that covers the database directory once we run
        # just present to allow for path-building to start with
        '_dscan'        => new File::DirScan( 'directory' => '/' ),
        'interactive'   => (-t \*STDERR),

	'_timer'	=> $new,
        'dbh'           => undef,

        'loop'          => undef,

        '_handlers'     => [],

        '_cmds'         => {},

        '_sources'      => [],

        '_inputs'       => {},

        '_live'         => [],

        '_setsdir'      => undef,
        '_sets'         => {},

        } );

    $self->add_command_handlers( $self, {

            'list'      => 'set_list',
            'commands'  => 'command_list',

            'addset'    => 'addset',
            'newset'    => 'addset',

            'apply'     => 'apply_queues',

            'define'    => 'define_source',
            'enable'    => 'enable_source',
            'disable'   => 'disable_source',
            'sources'   => 'list_sources',

            'live'      => 'live_mode',

            } );

    # Fetch all additional commands
    #my @subs = $self->_subcmds( 'main' => $self );
    #$self->_handlers( \@subs );
    my (@subs,$h);
    foreach( $self->_subcmds )
    {
        #push @subs, new $_( 'main' => $self );
        $h = new $_( 'main' => $self );
        #print $h->Dump;
        #print Dumper($h);
        push @subs, $h;
    }
    $self->_handlers( \@subs );

    # Fetch all input source handlers
    my (@inps,$inp,$bn,%ihash);
    foreach $inp( $self->_inpmods )
    {
        #print STDERR "Input found $inp\n";
        $bn = $inp;
        $bn =~ s/.*://;
        $ihash{$inp} = $inp;
        $ihash{$bn} = $inp;
    }
    $self->_inputs( \%ihash );

    #print STDERR Dumper( \%ihash );

    return $self;
}

sub
DESTROY
{
    my $self = shift;
    $self->timer->printend
	if $self->timings && $self->timer;
}

sub
die
{
    my $self = shift;
    if ($self->debug)
    {
        my $trace = Devel::StackTrace->new;
        die shift. "\n". $trace;
    }
    else
    {
        die shift;
    }
}

sub
print
{
    my $self = shift;
    print join( '', @_ ), "\n";
}

sub
_known_input_handler
{
    my $self = shift;
    my $nm = shift;
    #print STDERR "_known_input_handler: ",Dumper( $self->_inputs );
    return $self->_inputs->{$nm} || undef;
}


sub
add_command_handlers
{
    my $self = shift;
    my $handler = shift;

    my $cmd = shift;

    foreach my $k( keys %$cmd )
    {
        $self->_cmds->{$k} = {
                'handler'   => $handler,
                'method'    => $cmd->{$k},
                'command'   => $k,
            };
    }
}

sub
add_handler
{
    my $self = shift;
    my $srcs = $self->_handlers;
    push @$srcs, @_;
    $self->_handlers( $srcs );
}

sub
add_source_handler
{
    my $self = shift;
    my $srcs = $self->_sources;
    push @$srcs, @_;
    $self->sources( $srcs );
}

sub
newtimer
{
    my $self = shift;
    my $rv = new App::IPSetMgr::Util::Timer( shift );
    $rv->printstart( @_ )
	if $self->timings;
    return $rv;
}

sub
endtimer
{
    my $self = shift;
    my $timer = shift;
    $timer->printend( @_ )
	if $self->timings;
}

sub
run
{
    my $self = shift;

    my ($cmd,$method,$timer);

    $timer = $self->newtimer( 'run' );

    $self->command( 'apply' )
        if ! $self->command && $self->apply;

    $self->command( 'list' )
        if ! $self->command;

    $self->die( 'Unknown command '.$self->command )
        if ! exists $self->_cmds->{$self->command};

    # Now initialise stuff
    $self->preflight_check() || $self->die( "Unable to open DB" );

    # and preflight for everybody else
    foreach( @{$self->_handlers} )
    {
        # bounce std flags into handlers
        $_->debug( $self->debug );
        $_->verbose( $self->verbose );
        $_->preflight_check;
    }

    # and on with the meat
    $cmd = $self->_cmds->{$self->command};
    $method = $cmd->{'method'};
    $self->endtimer( $timer, " - applying method $method" );
    #$cmd->{'handler'}->main( undef );
    #print Dumper($cmd->{'handler'});
    #print $cmd->{'handler'}->Dump;
    $cmd->{'handler'}->$method( @ARGV );
    $self->endtimer( $timer, " - completed method $method" );

    return;
}


#################################################################
#################################################################
##
## somewhat meta, but part of help eventually

sub
command_list
{
    my $self = shift;
    foreach my $cmd( sort keys %{$self->_cmds} )
    {
        print "Command $cmd\n";
    }
}


#################################################################
#################################################################
##
## And a service-like mode

sub
live_mode
{
    my $self = shift;

    my ($sources, @handlers, $input, $class, $source);

    # fetch queue drivers for all queues

    ## Read all active sources as objects
    $sources = $self->_fetch_all_sources( 1, 1 );
    #print Dumper($sources);

    ## instantiate
    foreach $source( @$sources )
    {
        $class = $source->handler;
        $input = $class->new(
                'main'          => $self,
                'source'        => $source,

                # let the hash in
                $source->params,

                # after the source params, so they only provide default
                'debug'         => $self->debug,
                'verbose'       => $self->verbose,
            );

        # And preflight it
        $input->preflight_check;
        push @handlers, $input;
    }

    $self->_live( \@handlers );

    local $| = 1;
    $self->loop( Proc::Simple::Loop->new( 'poll_period', $self->poll_period ) );

    # Setup signal handlers
    $App::IPSetMgr::interrupt = 0;
    $SIG{TERM} = \&_catch_sig;
    $SIG{INT} = \&_catch_sig;

    $self->loop->run( \&live_loop, $self );

    $self->print( "completing shutdown" );

    return;
}

sub
_catch_sig
{
    $App::IPSetMgr::interrupt++;
}


sub
live_loop
{
    my $self = shift;
    $self->loop->stop()
        if $App::IPSetMgr::interrupt;

    foreach my $handler( @{$self->_live} )
    {
        $handler->poll;
        last if $App::IPSetMgr::interrupt;
    }
    $self->loop->stop()
        if $App::IPSetMgr::interrupt;
}




#################################################################
#################################################################

sub
__ip_is_private
{
    my $ip = shift;
    return (   $ip =~ m/^10\./
            or $ip =~ m/^172\.(1[6789]|2[0-9]|3[01])\./
            or $ip =~ m/^192\.168/
            or $ip =~ m/^169\.254/
            or $ip =~ m/^127\./
            or $ip =~ m/^::/
            or $ip =~ m/^fe[0-9a-f]0::/
            or $ip =~ m/^ff[0-9a-f][0-9a-f]::/
           );
}

sub
__pure_ip_family
{
    my $ip = shift;

    my $l = ref($ip) ? $ip : App::IPSetMgr::Util::IP->new( $ip );

    #print Dumper($l);
    print STDERR "IP: $ip - $l\n"
    if ! $l;

    return ( $l->ip, $l->broadcast, $l->family );
}

sub
db_warn
{
    my $self = shift;
    if ( $self->dbh->errstr )
    {
        print STDERR "DB: ", ($_[0] || ''), $self->dbh->errstr, "\n";
        $self->die if $_[1];
    }
}


#################################################################
#################################################################

sub
_init_dir
{
    my $self = shift;

    my $dir = shift;
    my $desc = shift;

    return 1
        if -d $dir;

    my $parent = dirname($dir);

    $self->die( "Cannot create $desc directory as parent does not exist\n" )
        if ! -d $parent;

    mkdir $dir, 0700;
    $self->die( "Cannot create $desc directory" )
        if ! -d $dir;
}

sub
preflight_check
{
    my $self = shift;

    my ($dbh,$dir,$gotdir,$rawsets,$sets);

    $self->_dscan( new File::DirScan( 'directory' => dirname( $self->database ) ) );

    # just in case it was already set
    $dbh = $self->dbh;

    if ( ! $dbh )
    {

        if ( ! -f $self->database )
        {
            $dir = dirname($self->database);
            $gotdir = ( -d $dir );
            if ( ! $self->init )
            {
                $self->die( $gotdir
                   ? "Database does not exist and --init not specified\n"
                   : "Directory for database ($dir) does not exist and --init not specified\n"
                   );
            }
            else
            {
                $self->_init_dir( dirname($self->database), 'database' );
            }
            $self->die( "Directory for database ($dir) does not exist\n" )
                if ! $gotdir;
        }

        $dbh = DBI->connect( 'dbi:SQLite:dbname='.  $self->database,
                                '', '',
                                { RaiseError => 0, PrintError => 0, AutoCommit => 1 },
                                );
        if ($dbh)
        {
            # OK, now we know about it
            $self->set( 'dbh', $dbh );

            $dbh->do( 'create table if not exists sets(
                setname text not null unique,
                comment text
                );' );
            $self->db_warn('failed to create table sets',1);
            $dbh->do( 'create unique index if not exists sets_setname_idx on sets( setname );' );
            $self->db_warn('failed to create index sets_setname_idx on table sets',1);

            # input sources
            $dbh->do( 'create table if not exists sources(
                name text not null unique,
                handler text not null unique,
                file text,
                source text,
                comment text,
                queue text,
                params_j text,
                active integer default 0
                );' );
            $self->db_warn('failed to create table sources',1);
            $dbh->do( 'create unique index if not exists source_name_idx on sources( name );' );
            $self->db_warn('failed to create index source_name_idx on table sources',1);

            # Now init some sets
        }
        else
        {
            $self->die( "Unable to open database - ", $DBI::errstr );
            exit 1;
        }
        $self->set( 'dbh', $dbh );
    }

    # Initialise this every run
    $self->_setsdir( $self->_dscan->build_path( dirname($self->database), '/sets' ) );
    $self->_init_dir( $self->_setsdir, 'sets database' );

    # Load details of all existing sets
    $rawsets = $self->dbh->selectall_arrayref( "SELECT * from sets order by setname", { Slice => {} } );
    $self->db_warn;
    map { $self->_new_set_obj_from_db_row( $_ ); } @$rawsets;

    return $dbh;
}

#################################################################
#################################################################
##
## directly set related stuff
##

sub
__valid_setname
{
    shift if ref($_[0]);
    my $v = shift;
    return ( $v =~ m/^[\w_]+$/ );
}

sub
_create_set_record
{
    my $self = shift;
    my $setname = shift;
    my $comment = shift;

    my ($row);

    # cannot use returning clause as primary system only has v3.34 (needs to be v.3.35.0)
    #my $rv = $self->dbh->selectrow_hashref( "insert into sets(setname, comment ) values(?,?)
    #                on conflict (setname) do nothing returning *", undef,
    #            $queue, $comment );

    $self->dbh->do( "insert into sets(setname, comment ) values(?,?)
                    on conflict (setname) do nothing", undef,
                $setname, $comment );
    $self->db_warn( 'Failed set create', 1 );

    $row = $self->dbh->selectrow_hashref( "select * from sets where setname = ?",
                                              { Slice => {} }, $setname
                                          );
    $self->db_warn( 'Failed set create', 1 );

    return $self->_new_set_obj_from_db_row( $row );
}

sub
_new_set_obj_from_db_row
{
    my $self = shift;
    my $row = shift;

    my ($set,$setname);

    $self->die( "Invalid setname $setname in set record". Dumper( $row ) )
        if ! __valid_setname( $setname = $row->{'setname'} );

    $set = new App::IPSetMgr::Set(
            'main'      => $self,
            'debug'     => $self->debug,
            'verbose'   => $self->verbose,
            'setname'   => $setname,
            'database'  => $self->_dscan->build_path( $self->_setsdir, $setname. '.db' ),
            $row,
            );
    
    # since we always place these in the known sets, do it immediately
    $self->_sets->{$set->setname} = $set;
    $set->preflight_check;
    return $set;
}

sub
_fetch_all_queues
{
    my $self = shift;
    my $rv = $self->dbh->selectall_arrayref( "SELECT * from sets order by setname", { Slice => {} } );
    $self->db_warn;
    return $rv;
}


sub
_fetch_pure_ip_queue
{
    my $self = shift;
    my $pure_ip = shift;
    my $queue = shift;

    my $rv = $self->dbh->selectrow_hashref( "select * from ip_entries where queue = ? and ip_addr = ?",
                    undef, $queue, $pure_ip );

    return $rv;
}

sub
_fetch_ip_queue
{
    my $self = shift;
    my $ip = shift;
    my $queue = shift;

    my ($pure, $family);

    ($ip, $pure, $family) = __pure_ip_family( $ip );

    return $self->_fetch_pure_ip_queue( $pure, $queue );
}

sub
flush_ip_entries_for_queue
{
    my $self = shift;
    my $queue = shift;

    $self->dbh->do( "delete from ip_entries where queue = ?", undef, $queue );

    return 1;
}

sub
FlushQueueSource
{
    my $self = shift;
    my $queue = shift;
    my $src = shift;

    $self->dbh->do( "delete from ip_entries where queue = ? and source = ?", undef, $queue, $src );
    $self->db_warn( "Unable to FlushQueueSource( $queue, $src ) " );

    return 1;
}


sub
_del_ip
{
    my $self = shift;
    my $ip = shift;
    my $queue = shift;

    $self->dbh->do( "delete from ip_entries where queue = ? and ip_orig = ?", undef, $queue, $ip );
    $self->db_warn( "Unable to delete ip_entries( $queue, $ip ) " );

    return;
}

sub
DeleteIPEntriesForQueue
{
    my $self = shift;
    my $queue = shift;

    my ($ip,$pure,$family);

    foreach my $ip( @_ )
    {
        print STDERR "Failed inputs ", Dumper(@_)
            if ! $ip;
        ($ip, $pure, $family) = __pure_ip_family( $ip );

        $self->dbh->do( "delete from ip_entries where queue = ? and ip_orig = ?", undef, $queue, $pure );
        $self->db_warn( "Unable to delete ip_entries( $queue, $pure ) " );
    }

    return 1;
}

sub
AddIPEntriesForQueue
{
    my $self = shift;
    my $queue = shift;
    my $comment = shift || '';
    my $src = shift || '';

    my ($ip,$pure,$family);

    foreach my $ip( @_ )
    {
        ($ip, $pure, $family) = __pure_ip_family( $ip );

        $self->dbh->do( "insert into ip_entries( queue, ip_addr, ip_orig, ip_family, ip_src, ip_comment)
                        values(?,?,?,?,?,?) on conflict (queue,ip_addr) do nothing", undef,
                    $queue, $pure, $ip, $family, $src, $comment );

        $self->db_warn( "Unable to insert ip_entries( $queue, $pure ) " );
    }

    return 1;
}

sub
_add_ip
{
    my $self = shift;
    my $queue = shift;
    my $ip = shift;
    my $comment = shift || '';
    my $src = shift || '';
    my $bulk = shift || 0;

    my ($pure, $family);

    ($ip, $pure, $family) = __pure_ip_family( $ip );

    $self->dbh->do( "insert into ip_entries( queue, ip_addr, ip_orig, ip_family, ip_src, ip_comment)
                    values(?,?,?,?,?,?) on conflict (queue,ip_addr) do nothing", undef,
                $queue, $pure, $ip, $family, $src, $comment );

    $self->db_warn( "Unable to insert ip_entries( $queue, $pure ) " );

    return $bulk ? 1 : $self->_fetch_pure_ip_queue( $pure, $queue );
}
sub
_fetch_queue_ip_entries
{
    my $self = shift;
    my $queue = shift;
    my $family = shift;
    my $offset = shift;

    my $t0 = [gettimeofday];
    #my $rows = $self->dbh->selectall_arrayref(
    #    "SELECT ip_orig from ip_entries where queue = ? and ip_family = ? order by ip_addr limit 1000 offset ?",
    #    { Slice => {} }, $queue, $family, $offset );
    my ($rows);

    if ($offset)
    {
        return undef;
    }

    $rows = $self->dbh->selectall_arrayref(
        "SELECT ip_orig from ip_entries where queue = ? and ip_family = ?",
        { Slice => {} }, $queue, $family );
    my $elapsed = tv_interval ( $t0, [gettimeofday]);
    print STDERR "_fetch_queue_ip_entries: offset: $offset  rows: ", scalar(@$rows), " in $elapsed\n";
    $self->db_warn;
    return scalar(@$rows) ? $rows : undef;
}

sub
_apply_queue_family
{
    my $self = shift;
    my $queue = shift;
    my $family = shift;
    my $applyto = shift;

    my ( $sth, $rv, $cnt, $offset, $row, $rows );

    # not got an efficient cursor-like limit/offset
    # syntax worked out yet.
    # will keep this code in preparation, but for
    # now we let the fetch routine grab everything
    # at once, and then nothing.
    $offset = 0;

    while( ( $rows = $self->_fetch_queue_ip_entries( $queue->{'queue'}, $family, $offset ) ) )
    {
        $offset += scalar( @$rows );
        my $t0 = [gettimeofday];
        while( ( $row = shift(@$rows) ) )
        {
            $applyto->apply( $row->{'ip_orig'} );
        };
        my $elapsed = tv_interval ( $t0, [gettimeofday]);
        print STDERR "Applied in $elapsed\n";
    };
    print STDERR "Return\n";

    return;
}

sub
_apply_these_queues
{
    my $self = shift;

    my ($nm, $queue, $all, $cnt, $shared, $offset, $apply4, $apply6 );

    foreach $nm( @_ )
    {
        $queue = $self->fetch_queue( $nm, 1 );

        if ( ! $queue || ! $queue->{'queue'} )
        {
            print STDERR "Unknown queue - $nm\n";
            next;
        }

        print STDERR "QUEUE: ", Dumper( $queue );

        ## TODO: how to work with shared queues (nft) ??
        #
        $apply4 = App::IPSetMgr::Apply::IPSet->new(
                        'name' => $queue->{'queue_v4'},
                        'family' => '4',
                        'maxsize' => $queue->{'count_v4'} || 0,
                        'explicit_max' => $queue->{'maxelem_v4'} || 0,
                        );
        #print STDERR Dumper( $apply );
        print STDERR "start set 4 \n";
        $apply4->start_new_set;
        print STDERR "apply set 4 \n";
        $self->_apply_queue_family( $queue, '4', $apply4 );
        print STDERR "finish set 4 \n";
        $apply4->finish_new_set;
        undef $apply4;

        print STDERR "Now for V6\n";


        $apply6 = App::IPSetMgr::Apply::IPSet->new(
                        'name' => $queue->{'queue_v6'},
                        'family' => '6',
                        'maxsize' => $queue->{'count_v6'} || 0,
                        'explicit_max' => $queue->{'maxelem_v6'} || 0,
                        );
        #print STDERR Dumper( $apply6 );
        $apply6->start_new_set;
        $self->_apply_queue_family( $queue, '6', $apply6 );
        $apply6->finish_new_set;
        undef $apply6;

    }
}


#################################################################
#################################################################
##
## std input validation

sub
require_valid_setname
{
    my $self = shift;
    my $setname = shift || $self->setname;

    $self->die( 'No set name supplied' )
        if ! defined $setname;

    $self->die( 'Unknown setname - '. $setname )
        if ! exists $self->_sets->{$setname};

    return $self->_sets->{$setname};
}


#################################################################
#################################################################
##
## Commands
##
## Each receives the remaining @ARGV as @_
##
## Should return 0 on success
## non-zero on failure (or exit via die)
##
#################################################################
#################################################################

#################################################################
#################################################################
##
## Output list of known sets.
##

sub
set_list
{
    my $self = shift;
    # if params, list contents ??

    #my $rv = $self->_fetch_all_queues();

    foreach ( values %{$self->_sets} )
    {
        print 'Set ', $_->setname, ' - ', $_->comment, "\n";
    }
    return 0;
}

#################################################################
#################################################################
##
## Add new set
##

sub
addset
{
    my $self = shift;

    $self->die( 'No set name supplied' )
        if ! $self->setname;
    $self->die( 'Set already exists' )
        if exists $self->_sets->{$self->setname};

    my $rv = $self->_create_set_record( $self->setname, $self->comment );

    print STDERR $rv->Dump
        if $rv;

    return ($rv) ? 0 : 1;
}

sub
apply_queues
{
    my $self = shift;

    my %applied;

    if ( $self->queue )
    {
        if ( $self->queue eq 'ALL' )
        {
            my $queues = $self->_fetch_all_queues;
            $self->_apply_these_queues( map { $applied{$_->{'queue'}} = 1; $_->{'queue'}; } @$queues );
        }
        else
        {
            $self->_apply_these_queues( $self->queue );
            $applied{$self->queue} = 1;
        }
    }
    foreach(@_)
    {
        # silently skip if already handled
        next if exists $applied{$_};
        $self->_apply_these_queues( $_ );
        $applied{$_} = 1;
    }

    return 0;
}

#################################################################
#################################################################

sub
_source_params_decode
{
    my $self = shift;
    my $params = shift || '{}';

    my ($json,$rv);
    # We have a text field that should be JSON.
    # convert to perl or return undef
    #
    $json = JSON->new;
    $json->relaxed(1);

    $self->die( "Params are not JSON formatted\n" )
        if ! ( $rv = $json->decode( $params ) );

    return $rv;
}

sub
_source_as_object
{
    my $self = shift;
    my $row = shift;
    return App::IPSetMgr::Source->new( 'main', $self,
                'params', $self->_source_params_decode( $row->{'params_j'} ),
                $row,
                # defaults if not set in params
                'debug'         => $self->debug,
                'verbose'       => $self->verbose,
            );
}

sub
_fetch_source_by_name
{
    my $self = shift;
    my $nm = shift;
    my $require = shift;

    my $rv = $self->dbh->selectrow_hashref( "select * from sources where name = ?",
                                              { Slice => {} }, $nm
                                          );
    $self->db_warn;
    $rv = $self->_source_as_object( $rv )
        if $rv;
    return $rv;
}

sub
_fetch_all_sources
{
    my $self = shift;
    my ($rv);
    $rv = $_[0]
        ? $self->dbh->selectall_arrayref( "SELECT * from sources where active > 0 order by name", { Slice => {} } )
        : $self->dbh->selectall_arrayref( "SELECT * from sources order by name", { Slice => {} } )
        ;
    $self->db_warn;
    @$rv = map { $self->_source_as_object( $_ ); } @$rv
        if $_[1];
    return $rv;
}


sub
define_source
{
    my $self = shift;

    #
    my ($src,$name,$queue,$handler,$params,$params_j,$json);

    $json = JSON->new;
    $json->relaxed(1);

    # name must not already exist
    $name = $self->name;
    $self->die( "Source named $name already exists\n" )
        if ( $src = $self->_fetch_source_by_name( $name ) );

    # if queue is named it must exist
    $self->require_valid_setname
        if $self->setname;

    $handler = $self->handler;
    $self->die( "Input handler not defined\n" )
        if ! $self->handler;
    # Is it known ?
    $self->die( "Unknown input handler - ". $self->handler )
        if ! ( $handler = $self->_known_input_handler( $self->handler ) );

    # Need validated params
    $params_j = $self->params;
    # and does it convert to perl ?
    $params = $self->_source_params_decode( $params_j ); # dies if valid

    # For convenience we will overlay all unset
    $params = Class::Accessorize::Common::merge_stacked_options( undef, $params,
        {
        'name'          => $name,
        'handler'       => $handler,
        'source'        => $self->source,
        'comment'       => $self->comment,
        'queue'         => $self->queue,
        'filename'      => $self->filename,
        } );

    #print STDERR "Params is now ", Dumper( $params );
    $params_j = $json->encode( $params );
    #print STDERR "Params as json $params_j\n";

    $self->dbh->do( "insert into sources(name,handler,source,comment,queue,params_j,active) values(?,?,?,?,?,?,false)", {},
                        $name, $handler, $self->source,
                        $self->comment, $self->queue,
                        $params_j );
    $self->db_warn( "define source failed ", 1 );

    print STDERR "Source $name has been created, inactive\n";
    return 0;
}

sub
__active_string
{
    return ($_[0] ? 'active':'inactive');
}

sub
_set_source_active
{
    my $self = shift;
    my $v = shift;

    my ($name,$src);

    # name must not already exist
    $name = $self->name;
    $self->die( "Source named $name does not exist\n" )
        if ! ( $src = $self->_fetch_source_by_name( $name ) );

    $self->dbh->do( "update sources set active = ? where name = ?", {}, $v, $name );
    $self->db_warn;

    print STDERR "Source $name is now ", __active_string($v), "\n";
    return 0;
}

sub enable_source  { my $self = shift; return $self->_set_source_active( 1 ); }
sub disable_source { my $self = shift; return $self->_set_source_active( 0 ); }

sub
list_sources
{
    my $self = shift;
    my $sources = $self->_fetch_all_sources;
    map {
        print "$_->{'name'}  $_->{'handler'}  $_->{'source'}  $_->{'comment'}  ",
            __active_string($_->{'active'}), "\n";
    } @$sources;
}

#################################################################
#################################################################

1;

#################################################################
#################################################################

__END__

=head1 NAME

B<ipsetmgr> - manage ip blocking

=head1 SYNOPSIS

ipsetmgr [options] --command cmd [parameters]


=head1 OPTIONS

=over 8

=back

=head1 VERSION

version 2.0


=cut

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
