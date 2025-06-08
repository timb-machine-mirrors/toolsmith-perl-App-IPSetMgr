#!/usr/bin/perl
#################################################################
#################################################################


use strict;


#################################################################
#################################################################
##
## class for ASN specifics
##
#################################################################
#################################################################

package App::IPSetMgr::Commands::ASN;

$App::IPSetMgr::Commands::ASN::VERSION = '1.0';

use App::IPSetMgr::Commands::base;
use base qw(App::IPSetMgr::Commands::base);

use File::Basename;
use IO::File;

use Net::IP;
use Net::CIDR ':all';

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

    my $self = $class->SUPER::new( shift || {}, @_,
            {
            # For access to parent properties/methods (like dbh)
            # MUST be present on init
            'main'      => undef,
            'verbose'   => 0,
            'debug'     => 0,

            # We maintain our own distinct DB as maintainance
            # can cause the file lock to be held for a long time
            # It will only be the smaller number of actioned asn
            # entries that will cause transfers into the main db
            'asndbh'    => undef,
            'dbhfname'  => undef,

            '_asn'      => undef,

            }
            );

    return undef
        if ! $self->main;

    $self->main->AddOptions( {
            'asndatabase=s'     => undef,

            # asn is verified as  /^(as)?\d+$/
            # and stored as digit only
            'asn=s'             => undef,

        } );


    # And install command handlers
    $self->main->add_command_handlers( $self,
        {
            ## AS Related commands
            #
            ## Load a new AS file, replace current contents
            ## should trigger revalidation of block/range/subnet entries
            'asnload'   => 'asnload',

            'asncleanup'=> 'asncleanup',
            'asnbuild'  => 'asnbuild',

            # add/remove a given AS
            # asn is verified as  /^(as)?\d+$/
            # and stored as digit only
            'asnqentry'  => 'asnqentry',

            # Simple shortcuts
            'asnblock'  => 'asnblock',
            'asnunblock'=> 'asnunblock',


            # given range should be included whilst in given AS
            'asnrange'  => 'asnrange',

            # given subnet should be included whilst in given AS
            'asnsubnet' => 'asnsubnet',
        } );

    return $self;
}

#################################################################
#################################################################
##


sub flush_ip_entries_for_queue { my $self = shift; return $self->main->flush_ip_entries_for_queue(@_); }


#################################################################
#################################################################

sub
preflight_check
{
    my $self = shift;

    # No need to SUPER

    my $asn = $self->main->asn;

    if ( defined $asn )
    {
        ## something supplied, validate and cook into local version
        #
        if ( ( $asn !~ m/^(asn?)?(\d+)/i ) )
        {
            die "ASN must be supplied as AS12345 or 12345\n";
        }
        $self->_asn( $2 );
    }
    $self->ensure_db;
}

sub
ensure_db
{
    my $self = shift;

    my ($dbh,$file);

    # we need a filename to open
    $file = $self->main->asndatabase;

    # We will assume the primary has done the complaining about existence and init
    $file = dirname($self->main->database) . '/asn.db'
        if ! $file;

    $self->dbhfname( $file );

    $dbh = DBI->connect( 'dbi:SQLite:dbname='.  $file,
                            '', '',
                        { RaiseError => 0, PrintError => 0, AutoCommit => 1 },
                        );

    $self->asndbh( $dbh );

    # Direct into supplied dbh
    # everything else must use object method

    # https://sqlite.org/lang_createtable.html
    # If an INSERT statement attempts to insert a NULL value
    # into a rowid or integer primary key column, the system
    # chooses an integer value to use as the rowid automatically.
    $dbh->do( 'create table if not exists asn_batch(
        batch_id integer primary key not null,
        load_dttm text not null,
        note text
        );' );
    $self->db_warn;

    $dbh->do( 'create table if not exists asn_info(
        asn integer primary key not null,
        batch_id integer not null default 0,
        country text not null,
        owner text no null,
        note text
        );' );
    $self->db_warn;
    $dbh->do( 'create unique index if not exists asninfo_asn_idx on asn_info( asn );' );
    $self->db_warn;

    $dbh->do( 'create table if not exists asn_range(
        batch_id integer not null default 0,
        lower_ip text not null,
        upper_ip text not null,
        asn integer not null
        );' );
    $self->db_warn;
    $dbh->do( 'create unique index if not exists asnrange_ips_idx on asn_range( lower_ip, upper_ip );' );
    $self->db_warn;
    $dbh->do( 'create index if not exists asnrange_lower_idx on asn_range( lower_ip );' );
    $self->db_warn;
    $dbh->do( 'create index if not exists asnrange_upper_idx on asn_range( upper_ip );' );
    $self->db_warn;
    $dbh->do( 'create index if not exists asnrange_asn_idx on asn_range( asn );' );
    $self->db_warn;

    # ASN blocks create their own named queues,
    # which should only be populated from these blocks
    $dbh->do( 'create table if not exists asn_q_entry(
        asn integer not null,
        queue text not null,
        note text
        );' );
    $self->db_warn;
    $dbh->do( 'create unique index if not exists asn_q_entry_idx on asn_q_entry( asn, queue );' );
    $self->db_warn;

    # TODO: define tables to allow blocking of
    #
    #  * a given range block of an asn
    #    addition requires the asn range exists or the subnet is in the asn
    #    removal occurs when the range changes
    #       investigate shrinkage when lower_ip or upper_ip entry
    #       is still part of the same asn, or just kill
    #
    #  * a given subnet of an asn
    #    addition requires the subnet is in the asn
    #    removal occurs when the subnet is no longer owned by the asn

    return 1;
}

#################################################################
#################################################################
##
##

sub
db_warn
{
    my $self = shift;
    print STDERR "ASNDB: ", ($_[0] || ''), $self->asndbh->errstr
        if $self->asndbh->errstr;
}

sub
_allocate_bid
{
    my $self = shift;

    my ($row,$time);

    $time = time;

    # Use the sqlite auto-fill mech (trigged by null insert on primary key)
    # to ensure we have a batch_id
    $self->asndbh->do( 'insert into asn_batch(batch_id,load_dttm,note) values(?,?,?)',
                    undef, undef, $time, 'loading '. shift || '' );
    $self->db_warn;

    $row = $self->asndbh->sqlite_last_insert_rowid();
    $self->db_warn;

    $row = $self->asndbh->selectrow_hashref( 'select * from asn_batch where batch_id = ?',
                    undef, $row );
    $self->db_warn;

    print STDERR "Allocating batch id ". $row->{'batch_id'}. "\n";
    return $row->{'batch_id'};
}

sub
_fetch_last_bid
{
    my $self = shift;
    my ($row);
    $row = $self->asndbh->selectrow_hashref( 'select * from asn_batch order by load_dttm desc limit 1', undef );
    $self->db_warn;
    return $row->{'batch_id'};
}

sub
_remove_old_bid
{
    my $self = shift;
    my $bid = shift;

    # delete all old batch
    $self->asndbh->do( 'delete from asn_batch where batch_id != ?', undef, $bid );
    $self->db_warn;
}

sub
_remove_old_asn
{
    my $self = shift;
    my $bid = shift;

    # delete all old asn
    $self->asndbh->do( 'delete from asn_info where batch_id != ?', undef, $bid );
    $self->db_warn;
}

sub
_fetch_asn
{
    my $self = shift;
    my $asn = shift;
    my $rv = $self->asndbh->selectrow_hashref( "select * from asn_info where asn = ?",
                                              { Slice => {} }, $asn
                                          );
    $self->db_warn;
    return $rv;
}



sub
_ranges_for_asn
{
    my $self  = shift;
    my $asn   = shift;
    my $ranges = $self->asndbh->selectall_arrayref( "select * from asn_range where asn = ?", { Slice => {} }, $asn );
    $self->db_warn;
    return $ranges;
}

sub
_fetch_asn_q_entry_for_queue
{
    my $self = shift;
    my $asn   = shift;
    my $queue   = shift;
    my $asn_q_entry = $self->asndbh->selectrow_hashref( "select * from asn_q_entry where asn = ? and queue = ?",
                        { Slice => {} }, $asn, $queue );
    $self->db_warn;
    return $asn_q_entry;
}

sub
_blocks_for_asn
{
    my $self = shift;
    my $asn   = shift;
    my $blocks = $self->asndbh->selectall_arrayref( "select * from asn_q_entry where asn = ?", { Slice => {} }, $asn );
    $self->db_warn;
    return $blocks;
}

sub
_select_all_asn_not_updated
{
    my $self = shift;
    my $retiring = shift;

    # after loading a batch we need to deal with all dead asn
    my $rv = $self->asndbh->selectall_hashref( 'select * from asn_info where batch_id != ?',
                                            'asn', undef, $retiring );
    $self->db_warn;

    return $rv;
}

sub
_select_all_asn
{
    my $self = shift;

    my $rv = $self->asndbh->selectall_hashref( 'select * from asn_info', 'asn' );
    $self->db_warn;

    return $rv;
}

sub
_upsert_asn_cidr
{
    my $self = shift;
    my $bid = shift;
    my $asn = shift;

    my ($cp,$ip);

    foreach $ip( @_ )
    {
        $cp = new Net::IP( $ip );
        if ( $cp )
        {
            $self->upsert_asn_range( $bid, $cp->ip, $cp->last_ip, $asn, 0 );
        }
        else
        {
            print STDERR "Cannot parse cidr $ip\n";
        }
    }
    return undef;
}

sub
__new_ip_and_type
{
    my $ip = shift;
    my ($lip,$ltt,$lt);

    $lip = new Net::IP( $ip );
    $ltt = $lip->iptype();

    $lt = (($ltt ne 'PUBLIC') && ($ltt ne 'GLOBAL-UNICAST')) ? 1:0;

    return ($lip,$ltt,$lt);
}

sub
upsert_asn_range
{
    my $self = shift;
    my $bid = shift;
    my $lower_ip = shift;
    my $upper_ip = shift;
    my $asn = shift;
    my $fetch = shift || 0;

    my ($rv,$lt,$ut,$lip,$uip,$ltt,$utt);

    ## Current source mixes types to produce larger ranges
    ## To simplify we will use the following rules.
    ##
    ## * if the lower and upper are both PUBLIC we use this.
    ## * if neither the lower or upper are PUBLIC we ignore this
    ## * on a mixture of PUBLIC and something else we convert
    ##   to CIDRs and then evaluate each range by the same rules.
    ##
    ## Of course, IPV6 doesn't have anything as clean as PUBLIC
    ## but instead likes "GLOBAL-UNICAST', so we use a generator
    ## function to handle any checks to single source

    ($lip,$ltt,$lt) = __new_ip_and_type( $lower_ip );
    ($uip,$utt,$ut) = __new_ip_and_type( $upper_ip );

    if ( $lt || $ut )
    {
        # Some discrepancy, dig deeper

        if ( $lt && $ut )
        {
            print STDERR "Ignoring $lower_ip($ltt/$lt) - $upper_ip($utt/$ut)\n";
            return undef;
        }
        # No PUBLIC at all, quietly ignore
        return undef
            if $lt && $ut;

        # Mixture
        print STDERR "Investigating $lower_ip($ltt/$lt) - $upper_ip($utt/$ut)\n";

        my ($basecidr,$slip,$ulip,@l,$c,$cp);

        # so, a mix, so split and recurse
        @l = Net::CIDR::range2cidr( $lower_ip. '-'. $upper_ip );

        # But if there is only one, we have to manually split and recurse
        if ( scalar( @l ) < 2 )
        {
            # split the range by using a larger mask
            if ( ! ($basecidr = new Net::IP( $l[0] )) )
            {
                print STDERR "Could not cidr $l[0]\n";
                return undef;
            }

            #$slip = new Net::IP( $basecidr->ip. '/'. ( $basecidr->mask + 1 ) );
            #$ulip = new Net::IP( $basecidr->last_ip. '/'. ( $basecidr->mask + 1 ) );

            #$self->upsert_asn_range( $bid, $slip->ip, $slip->last_ip, $asn, 0 );
            #$self->upsert_asn_range( $bid, $ulip->ip, $ulip->last_ip, $asn, 0 );

            $self->_upsert_asn_cidr( $bid, $asn,
                                $basecidr->ip. '/'. ( $basecidr->mask + 1 ),
                                $basecidr->last_ip. '/'. ( $basecidr->mask + 1 ) );
            print STDERR "Split range to larger mask\n";
        }
        else
        {
            # normal stuff
            $self->_upsert_asn_cidr( $bid, $asn, @l );
            print STDERR "Split range to cidr set\n";
        }
        return undef;
    }

    # cannot use returning clause as primary system only has v3.34 (needs to be v.3.35.0)
    #my $rv = $self->asndbh->selectrow_hashref( "insert into asn_range(batch,lower_ip,upper_ip,asn) values(?,?,?,?)
    #        on conflict( lower_up, upper_ip ) do update set batch = excluded.batch, asn = excluded.asn
    #        returning *",
    #        undef, $bid, $lower_ip, $upper_ip, $asn );

    $self->asndbh->do( "insert into asn_range(batch_id,lower_ip,upper_ip,asn) values(?,?,?,?)
            on conflict( lower_ip, upper_ip ) do update set batch_id = excluded.batch_id, asn = excluded.asn",
            undef, $bid, $lower_ip, $upper_ip, $asn );
    $self->db_warn;

    if ($fetch)
    {
        $rv = $self->asndbh->selectrow_hashref( "select * from asn_range where lower_ip = ? and upper_ip = ?",
                            undef, $lower_ip, $upper_ip );
        $self->db_warn;
    }

    return $rv;
}

sub
add_asn
{
    my $self = shift;
    my $hash = shift;

    my ( $batch, $asn, $cc, $desc, $note ) = @_;

    #my $row = $self->asndbh->selectrow_hashref(
    #                'insert into asn_info( batch_id, asn, country, owner, note )
    #                    values(?,?,?,?,?) returning *',
    #                undef, $batch, $asn, $cc, $desc, $note || '' );
    $self->asndbh->do( 'insert into asn_info( batch_id, asn, country, owner, note ) values(?,?,?,?,?)',
                    undef, $batch, $asn, $cc, $desc, $note || '' );
    $self->db_warn;

    my $row = $self->asndbh->selectrow_hashref( 'select * from asn_info where asn = ?', undef, $asn );
    $self->db_warn;

    $hash->{$asn} = $row
        if $hash && $row;

    return;
}

sub
know_asn
{
    my $self = shift;
    my $hash = shift;

    my ( $batch, $asn, $cc, $desc, $note ) = @_;

    if ( exists $hash->{$asn} )
    {
        if ( $hash->{$asn}->{'batch_id'} != $batch )
        {
            $self->asndbh->do( 'update asn_info set batch_id = ? where asn = ?', undef, $batch, $asn );
            $self->db_warn;
            $hash->{$asn}->{'batch_id'} = $batch;
        }
    }
    else
    {
        $self->add_asn( $hash, $batch, $asn, $cc, $desc, $note );
    }
}


sub
_generate_all_asn_entry_queue
{
    my $self = shift;

    my ($allasn, $flushed, $asn, $blocks, $block, $ranges, $range, $queue, $cidr );

    # And now for simplicity we regenerate everything
    $allasn = $self->_select_all_asn; # all known asn as hash keyed by asn
    $flushed = {};
    foreach $asn( keys %$allasn )
    {
        $blocks = $self->_blocks_for_asn( $asn );
        $ranges = $self->_ranges_for_asn( $asn );

        foreach $block( @$blocks )
        {
            $queue = $block->{'queue'};

            # to ensure we don't wipe out previous work
            # flush each queue the first block we meet
            $flushed->{$queue} = $self->flush_ip_entries_for_queue( $queue )
                if ! exists $flushed->{$queue};

            # add all the queue entries for these ranges
            foreach my $range( @$ranges )
            {
                $self->main->AddIPEntriesForQueue( $queue, '', '',
                         Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) );
            }
        }
    }
}

sub
_fetch_all_asn_entry_queue
{
    my $self = shift;
    my $rv = $self->asndbh->selectall_arrayref( "select distinct(queue) from asn_q_entry order by queue",
                                              { Slice => {} } );
    $self->db_warn;
    return $rv;
}

sub
_flush_all_asn_entry_queue
{
    my $self = shift;

    my $blkq = $self->_fetch_all_asn_entry_queue(@_);

    foreach( @$blkq )
    {
        $self->flush_ip_entries_for_queue( $_->{'queue'} );
    }
    return;
}

sub
_remove_asn_q_entry_ip_entries
{
    my $self = shift;
    my $asn = shift;
    my $queue = shift;
    my $ranges = shift || $self->_ranges_for_asn( $asn );

    # add all the queue entries for these ranges
    foreach my $range( @$ranges )
    {
        # Now get cidr set
        $self->main->DeleteIPEntriesForQueue( $queue,
                 Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) );
    }
    return;
}

sub
_add_asn_q_entry_ip_entries
{
    my $self = shift;
    my $asn = shift;
    my $queue = shift;
    my $ranges = shift || $self->_ranges_for_asn( $asn );

    # add all the queue entries for these ranges
    if ( $asn )
    {
        foreach my $range( @$ranges )
        {
            $self->main->AddIPEntriesForQueue( $queue, '', '',
                     Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) );
        }
    }
    else
    {
        # Special version for ASN == 0 (Non-routed)
        # filter out all rfc1918 addresses
        foreach my $range( @$ranges )
        {
            $self->main->AddIPEntriesForQueue( $queue, '', '',
                    map { __ip_is_private( $_ ) ? () : $_ }
                        Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) );
        }
    }
    return;
}

sub
_regenerate_all_asn_entry_queue
{
    my $self = shift;

    my ($allasn, $flushed, $asn, $blocks, $block, $ranges, $range, $queue, $cidr );

    # And now for simplicity we regenerate everything
    $self->_flush_all_asn_entry_queue;
    $allasn = $self->_select_all_asn; # all known asn as hash keyed by asn
    $flushed = {};
    foreach $asn( keys %$allasn )
    {
        $blocks = $self->_blocks_for_asn( $asn );
        $ranges = $self->_ranges_for_asn( $asn );

        foreach $block( @$blocks )
        {
            $self->_add_asn_q_entry_ip_entries( $asn, $block->{'queue'}, $ranges );
        }
    }
}

sub
apply_all_asn_queue
{
    my $self = shift;

    my $blkq = $self->_fetch_all_asn_entry_queue;

    ## And now we can signal to reapply all those queues
    foreach( @$blkq )
    {
        $self->main->_apply_these_queues( $_->{'queue'} );
    }
}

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


## bulkload an ASN file.
## format of file is assumed to be a tab-sep
##
## * lower_ip
## * upper_ip
## * AS
## * country code
## * description

sub
_asnfileload
{
    my $self = shift;

    my ( $file,$fh, $bid,$line,$allasn,$allasnblock,
        $retired, $row, $lower,$upper,$asn,$cc,$desc);

    $file = $self->filename;

    if ( ! -f $file )
    {
        # huh ?
        print STDERR "File $file does not exist\n";
        return undef;
    }
    # look into using /usr/share/perl5/IO/Uncompress/AnyUncompress.pm
    # perl-IO-Compress
    #         my $z = new IO::Uncompress::AnyUncompress $input [OPTS]
    #         or die "IO::Uncompress::AnyUncompress failed: $AnyUncompressError\n";
    if ( ! ( $fh = IO::File->new( $file ) ) )
    {
        print STDERR "Unable to open file $file\n";
        return undef;
    }

    $bid = $self->_allocate_bid( $file );

    $allasn = $self->_select_all_asn; # all known asn as hash keyed by asn

    while( defined ( $line = $fh->getline ) )
    {
        chomp $line;
        ($lower,$upper,$asn,$cc,$desc) = split /\s+/, $line, 5;


        print STDERR "range: $lower $upper\n";


        # Filter out rfc1918 addresses
#                if ( ip_is_private( $lower )
#                   )
#               {
#                   # What about if the upper isn't?
#                   # or the upper is and the lower isn't ?
#                   print "Skipping $line\n"
#                       if $self->verbose;
#                   next;
#               }

        # ensure we know about this asn this load
        $self->know_asn( $allasn, $bid, $asn, $cc, $desc, '' );

        $self->upsert_asn_range( $bid, $lower, $upper, $asn, 0 );

    }
    $fh->close;

    return 1;
}

sub
asnload
{
    my $self = shift;

    my ( $file,$fh, $bid,$line,$allasn,$allasnblock,
        $retired, $row, $lower,$upper,$asn,$cc,$desc);


    $self->_asnfileload
        || return undef;

    ## Now deal with the consequences of this load
    #
    # * If an AS has gone, all blocks for that AS must go
    #
    print STDERR "Old ASN cleanup - begins\n";
    $self->_asncleanup( $bid );
    print STDERR "Old ASN cleanup - completes\n";

    # And now for simplicity we regenerate everything
    print STDERR "Regenerate all queue entries for ASN entries - begins\n";
    $self->_regenerate_all_asn_entry_queue;
    print STDERR "Regenerate all queue entries for ASN entries - completes\n";

    # and reapply ???
    $self->apply_all_asn_queue
        if $self->apply;

    return;
}

sub
_asncleanup
{
    my $self = shift;
    my $bid  = shift;

    my ($retired,$asn);

    print STDERR "_asncleanup: $bid\n"
        if $self->debug;

    ## Now deal with the consequences of this load
    #
    # * If an AS has gone, all blocks for that AS must go
    #
    $retired = $self->_select_all_asn_not_updated( $bid );
    foreach $asn( keys %$retired )
    {
        $self->_remove_asn( $asn );
    }

}

sub
asncleanup
{
    my $self = shift;

    my $bid = $self->_fetch_last_bid;

    return $self->_asncleanup( $bid );
}

sub
asnbuild
{
    my $self = shift;

    # And now for simplicity we regenerate everything
    $self->_regenerate_all_asn_entry_queue;

    # and reapply ???
    $self->apply_all_asn_queue
        if $self->apply;
}

sub
_remove_asn
{
    my $self  = shift;
    my $asn   = shift;

    my $blocks = $self->_blocks_for_asn( $asn );
    my $ranges = $self->_ranges_for_asn( $asn );

    foreach my $block( @$blocks )
    {
        # removes ip_entries and asn_q_entry entry
        $self->_unblockasnqueue( $asn, $block->{'queue'}, 1, $ranges );
    }

    # and finally remove the asn_info
    $self->asndbh->do( 'delete from asn_info where asn = ?', undef, $asn );
    $self->db_warn;

    return;
}

sub
_unblockasnqueue
{
    my $self   = shift;
    my $asn    = shift;
    my $queue  = shift;
    my $delete = shift;
    my $ranges = shift || $self->_ranges_for_asn( $asn );

    # Remove all the queue entries for these ranges
    foreach my $range( @$ranges )
    {
        # Now get cidr set
        $self->main->DeleteIPEntriesForQueue( $queue,
                 Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) );
    }
    # and remove the block
    $self->asndbh->do( 'delete from asn_q_entry where asn = ? and queue = ?', undef, $asn, $queue )
        if $delete;
    $self->db_warn;

    return;
}

sub
_asnadd
{
    my $self  = shift;
    my $asninfo   = shift;
    my $queueinfo = shift;
    my $note  = shift || '';

    my ($asnblock);

    print STDERR "_asnadd: Entry\n";

    # create internal queue if not exists
    $asnblock = $self->_fetch_asn_q_entry_for_queue( $asninfo->{'asn'}, $queueinfo->{'queue'} );

    if ($asnblock)
    {
        die "asn entry for ". $asninfo->{'asn'}. '/'. $queueinfo->{'queue'}. " already exists\n";
    }

    # we don't return anything from this insert, so ...
    $asnblock = $self->asndbh->do( 'insert into asn_q_entry(asn,queue,note) values(?,?,?)',
                    undef, $asninfo->{'asn'}, $queueinfo->{'queue'}, $note );
    $self->db_warn;

    if (!$asnblock)
    {
        die "asn entry for ". $asninfo->{'asn'}. '/'. $queueinfo->{'queue'}. " failed\n";
    }
    # create internal queue if not exists
    $asnblock = $self->_fetch_asn_q_entry_for_queue( $asninfo->{'asn'}, $queueinfo->{'queue'} );
    print Dumper( $asnblock );

    # create asn_q_entry row
    $self->_add_asn_q_entry_ip_entries( $asninfo->{'asn'}, $queueinfo->{'queue'} );

    $self->main->_apply_these_queues( $queueinfo->{'queue'} )
        if $self->apply;

}

sub
_asnremove
{
    my $self  = shift;
    my $asninfo   = shift;
    my $queueinfo = shift;
    my $note  = shift || '';

    my ($asnblock);
    print STDERR "_asnremove: Entry\n";

    # create internal queue if not exists
    $asnblock = $self->_fetch_asn_q_entry_for_queue( $asninfo->{'asn'}, $queueinfo->{'queue'} );

    die "No queue entry for ". $asninfo->{'asn'}. '/'. $queueinfo->{'queue'}. "\n"
        if ! $asnblock;

    # create internal queue if not exists
    $asnblock = $self->_fetch_asn_q_entry_for_queue( $asninfo->{'asn'}, $queueinfo->{'queue'} );
    print Dumper( $asnblock );

    # create asn_q_entry row
    $self->_remove_asn_q_entry_ip_entries( $asninfo->{'asn'}, $queueinfo->{'queue'} );

    $self->main->_apply_these_queues( $queueinfo->{'queue'} )
        if $self->apply;


}

sub
_asnqentry
{
    my $self = shift;
    my $queue = shift;

    my ($asn, $asninfo, $rv);

    $rv = 1;

    foreach $asn( @_ )
    {
        # verify asn
        $asninfo = $self->_fetch_asn( $asn );
        die "No asn $asn found\n"
            if !$asninfo;

        print Dumper($asninfo);

        $rv &&= $self->remove
              ? $self->_asnremove( $asninfo, $queue )
              : $self->_asnadd( $asninfo, $queue );
    }
    return $rv;
}

sub
asnblock
{
    my $self = shift;
    $self->remove( 0 );
    return $self->asnqentry( @_ );
}


sub
asnunblock
{
    my $self = shift;
    $self->remove( 1 );
    return $self->asnqentry( @_ );
}


sub
asnqentry
{
    my $self = shift;

    # we require an asn and a queue name
    my ($asninfo,$queue,$rv);

    $queue = $self->require_valid_queue;

    die "No ASN provided either as --asn XXXX or parameters\n"
        if ! defined $self->_asn && ! scalar(@_);

    $rv = 1;

    $rv &&= $self->_asnqentry( $queue, $self->_asn )
        if defined $self->_asn;

    $rv &&= $self->_asnqentry( $queue, @_ )
        if scalar( @_ );

    return $rv;
}


#################################################################
#################################################################
##
##


1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Commands::ASN> - asn data and asn queue management

=head1 SYNOPSIS

This module handles loading of ASN IP Range data and the
management of queues that contain range data for given ASN.

=head2 asnload

The asnload routine loads a given file which contains lines
containing the following fields separated by TAB characters

* Lower IP
* Upper IP
* ASN
* Country
* Owner Name

The data is loaded into two tables

* asn_info - a record for each distinct ASN
* asn_range - a record for each range with its ASN

Each time a file is loaded a batch_id is allocated and asn_info
and asn_range is inserted/updated with the current data and the
batch_id. This allows a post-load routines to handle purge/cleanup
of obsolete/removed items. These routines can be called
separately as asncleanup and asnbuild.

    ipsetmgr --command asnload --file ip2asn.tsv

=head2 asncleanup

Perform a prune of all non-current batch_id entries in asn_info
and asn_q_entry.

=head2 asnbuild

Flush and rebuild all queues referenced in asn_q_entry with the
current data from the asn_entry table.


=head2 asnqentry (asnblock/asnunblock)

Converts all asn_range records for the supplied ASN into CIDR-based
items and adds them to the supplied Q.

Addition to a queue,

    ipsetmgr --command asnqentry --queue q_asn_block [--asn XXXX] [ XXX, ...]

    ipsetmgr --command asnblock  --queue q_asn_block [--asn XXXX] [ XXX, ...]

and removal

    ipsetmgr --command asnqentry  --queue q_asn_block --remove [--asn XXXX] [ XXX, ...]

    ipsetmgr --command asnunblock --queue q_asn_block [--asn XXXX] [ XXX, ...]

At least one ASN must be supplied in all cases.


=head2 asnspecial

There are two special automatic asn/range functions that can be enabled/disabled.

The first is a set of ranges corresponding to private IP address which can be
used in a queue. This is helpful as the current ASN data source places these ranges
in ASN 0, marked as "Not routed".  Whilst correctly configured border gateways
would use this information to ensure private space was not routed to the
outside world this status is not appropriate within the border. To avoid problems
there

    ipsetmgr --command asnq1918 --queue q_asn_xcpt_1918

The other special is to handle Private Use ASNs as defined in RFC1930 and RFC6996.
As with private IP space, these are specifically border control issues and normal
servers should not meet these ranges unless they are internal. However, these have
been seen to appear on live data feeds in non-rfc1918 space and it may well be
appropriate to ensure they can be acted on.


=head1 VERSION

version 2.0


=cut

#################################################################
## vi: sw=4 et
#################################################################
