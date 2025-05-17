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

package App::IPSetMgr::ASN;

$App::IPSetMgr::ASN::VERSION = '1.0';

use Class::Accessorize::All;
use base qw(Class::Accessorize::All);

#use App::IPSetMgr::Util::IP;

use IO::File;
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
            }
            );

    return undef
        if ! $self->main;

    # And install command handled
    $self->main->add_command_handlers( $self,
        {
            ## AS Related commands
            #
            ## Load a new AS file, replace current contents
            ## should trigger revalidation of block/range/subnet entries
            'asnload'   => 'asnload',

            # add/remove a given AS
            # asn is verified as  /^(as)?\d+$/
            # and stored as digit only
            'asnentry'  => 'asnentry',

            # given range should be included whilst in given AS
            'asnrange'  => 'asnrange',

            # given subnet should be included whilst in given AS
            'asnsubnet' => 'asnsubnet',
        } );

    return $self;
}

sub
ensure_db
{
    my $self = shift;
    my $dbh = shift;

    # Direct into supplied dbh
    # everything else must use object method

    $dbh->do( 'create table if not exists asn_batch(
        batch_id integer primary key autoincrement,
        load_dttm text not null,
        note text
        );' );

    $dbh->do( 'create table if not exists asn_info(
        asn integer primary key not null,
        batch integer not null default 0,
        country text not null,
        owner text no null,
        note text
        );' );
    $dbh->do( 'create unique index if not exists asninfo_asn_idx on asn_info( asn );' );

    $dbh->do( 'create table if not exists asn_range(
        batch integer not null default 0,
        lower_ip text not null,
        upper_ip text not null,
        asn integer not null
        );' );
    $dbh->do( 'create unique index if not exists asnrange_ips_idx on asn_range( lower_ip, upper_ip );' );
    $dbh->do( 'create index if not exists asnrange_lower_idx on asn_range( lower_ip );' );
    $dbh->do( 'create index if not exists asnrange_upper_idx on asn_range( upper_ip );' );
    $dbh->do( 'create index if not exists asnrange_asn_idx on asn_range( asn );' );

    # ASN blocks create their own named queues,
    # which should only be populated from these blocks
    $dbh->do( 'create table if not exists asn_entry(
        asn integer not null,
        queue text not null,
        note text
        );' );
    $dbh->do( 'create unique index if not exists asn_entry_idx on asn_entry( asn, queue );' );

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
## Some elements are always in the parent

sub dbh         { my $self = shift; return $self->main->dbh(@_); }
sub filename    { my $self = shift; return $self->main->filename(@_); }
sub queue       { my $self = shift; return $self->main->queue(@_); }
sub asn         { my $self = shift; return $self->main->asn(@_); }
sub remove      { my $self = shift; return $self->main->remove(@_); }
sub fetchqueue  { my $self = shift; return $self->main->fetchqueue(@_); }


#################################################################
#################################################################
##
##

sub
_get_bid
{
    my $self = shift;
    my $row = $self->dbh->selectrow_hashref( 'insert into asn_batch(note) values(?) returning *',
                    undef, 'loading '. shift || '' );
    print STDERR "Allocating batch id ". $row->{'id'}. "\n";
    return $row->{'id'};
}

sub
_remove_old_bid
{
    my $self = shift;
    my $bid = shift;

    # delete all old batch
    $self->dbh->do( 'delete from asnraw where batch != ?', $bid );
}

sub
_remove_old_asn
{
    my $self = shift;
    my $bid = shift;

    # delete all old asn
    $self->dbh->do( 'delete from asn_info where batch != ?', $bid );
}

sub
_ranges_for_asn
{
    my $self  = shift;
    my $asn   = shift;
    my $ranges = $self->dbh->selectall_arrayref( "select * from asn_range where asn = ?", { Slice => {} }, $asn );
    return $ranges;
}

sub
_blocks_for_asn
{
    my $self = shift;
    my $asn   = shift;
    my $blocks = $self->dbh->selectall_arrayref( "select * from asn_entry where asn = ?", { Slice => {} }, $asn );
    return $blocks;
}

sub
_select_all_asn_not_updated
{
    my $self = shift;
    my $retiring = shift;

    # after loading a batch we need to deal with all dead asn
    my $rv = $self->dbh->selectall_hashref( 'select * from asn_info where batch != ?',
                                            'asn', undef, $retiring );

    return $rv;
}

sub
select_all_asn
{
    my $self = shift;

    my $rv = $self->dbh->selectall_hashref( 'select * from asn_info', 'asn' );

    return $rv;
}

sub
upsert_asn_range
{
    my $self = shift;
    my $bid = shift;
    my $lower_ip = shift;
    my $upper_ip = shift;
    my $asn = shift;

    my $rv = $self->dbh->selectrow_hashref( "insert into asn_range(batch,lower_ip,upper_ip,asn) values(?,?,?,?)
            on conflict( lower_up, upper_ip ) do update set batch = excluded.batch, asn = excluded.asn
            returning *",
            undef, $bid, $lower_ip, $upper_ip, $asn );

    return $rv;
}

sub
add_asn
{
    my $self = shift;
    my $hash = shift;

    my ( $batch, $asn, $cc, $desc, $note ) = @_;

    my $row = $self->dbh->selectrow_hashref(
                    'insert into asn_info( batch, asn, country, owner, note )
                        values(?,?,?,?,?) returning *',
                    undef, $batch, $asn, $cc, $desc, $note || '' );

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
        if ( $hash->{$asn}->{'batch'} != $batch )
        {
            $self->dbh->do( 'update asn_info set batch = ? where asn = ?', $batch, $asn );
            $hash->{$asn}->{'batch'} = $batch;
        }
    }
    else
    {
        $self->add_asn( $hash, $batch, $asn, $cc, $desc, $note );
    }
}


sub
generate_all_asn_entry_queue
{
    my $self = shift;

    my ($allasn, $flushed, $asn, $blocks, $block, $ranges, $range, $queue, $cidr );

    # And now for simplicity we regenerate everything
    $allasn = $self->select_all_asn; # all known asn as hash keyed by asn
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
            $flushed->{$queue} = $self->main->_flush_all_ip_for_queue( $queue )
                if ! exists $flushed->{$queue};

            # add all the queue entries for these ranges
            foreach my $range( @$ranges )
            {
                # Now get cidr set
                foreach $cidr( Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) )
                {
                    $self->main->_add_ip( $cidr, $queue );
                }
            }
        }
    }
}

sub
_fetch_all_asn_entry_queue
{
    my $self = shift;
    my $rv = $self->dbh->selectall_arrayref( "select distinct(queue) from asn_entry order by queue",
                                              { Slice => {} }, undef);
    return $rv;
}

sub
flush_all_asn_entry_queue
{
    my $self = shift;

    my $blkq = $self->_fetch_all_asn_entry_queue(@_);

    foreach( @$blkq )
    {
        $self->main->_flush_all_ip_for_queue( $_->{'queue'} );
    }
    return;
}

sub
_add_asn_entry_ip_entries
{
    my $self = shift;
    my $asn = shift;
    my $queue = shift;
    my $ranges = shift || $self->_ranges_for_asn( $asn );

    # add all the queue entries for these ranges
    foreach my $range( @$ranges )
    {
        # Now get cidr set
        foreach my $cidr( Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) )
        {
            $self->main->_add_ip( $cidr, $queue );
        }
    }
    return;
}

sub
regenerate_all_asn_entry_queue
{
    my $self = shift;

    my ($allasn, $flushed, $asn, $blocks, $block, $ranges, $range, $queue, $cidr );

    # And now for simplicity we regenerate everything
    $self->flush_all_asn_entry_queue;
    $allasn = $self->select_all_asn; # all known asn as hash keyed by asn
    $flushed = {};
    foreach $asn( keys %$allasn )
    {
        $blocks = $self->_blocks_for_asn( $asn );
        $ranges = $self->_ranges_for_asn( $asn );

        foreach $block( @$blocks )
        {
            $self->_add_asn_entry_ip_entries( $asn, $block->{'queue'}, $ranges );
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


## bulkload an ASN file.
## format of file is assumed to be a tab-sep
## 
## * lower_ip
## * upper_ip
## * AS
## * country code
## * description

sub
asnload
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
    if ( ! ( $fh = IO::File->new( $file ) ) )
    {
        print STDERR "Unable to open file $file\n";
        return undef;
    }

    $bid = $self->_get_bid( $file );

    $allasn = $self->select_all_asn; # all known asn as hash keyed by asn

    while( defined ( $line = $fh->getline ) )
    {
        chomp $line;
        ($lower,$upper,$asn,$cc,$desc) = split /\t/, $line;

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

        $row = $self->upsert_asn_range( $bid, $lower, $upper, $asn );

    }
    $fh->close;

    ## Now deal with the consequences of this load
    #
    # * If an AS has gone, all blocks for that AS must go
    #
    $retired = $self->_select_all_asn_not_updated( $bid );
    foreach $asn( keys %$retired )
    {
        $self->_remove_asn( $asn );
    }

    # And now for simplicity we regenerate everything
    $self->regenerate_all_asn_entry_queue;

    # and reapply ???
    $self->apply_all_asn_queue
        if $self->apply;

    return;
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
        # removes ip_entries and asn_entry entry
        $self->_unblockasnqueue( $asn, $block->{'queue'}, 1, $ranges );
    }

    # and finally remove the asn_info
    $self->dbh->do( 'delete from asn_info where asn = ?', $asn );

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
        foreach my $cidr( Net::CIDR::range2cidr( $range->{'lower_ip'}. '-'. $range->{'upper_ip'} ) )
        {
            $self->main->_del_ip( $cidr, $queue );
        }
    }
    # and remove the block
    $self->dbh->do( 'delete from asn_entry where asn = ? and queue = ?', $asn, $queue )
        if $delete;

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

    # create internal queue if not exists
    $asnblock = $self->_fetch_asn_entry( $asninfo->{'asn'}, $queueinfo->{'queue'} );

    if ($asnblock)
    {
        die "asn entry for ". $asninfo->{'asn'}. '/'. $queueinfo->{'queue'}. " already exists\n";
    }

    $asnblock = $self->dbh->selectrow_hashref( 'insert into asn_entry(asn,queue,note) values(?,?,?) returning *',
                    undef, $asninfo->{'asn'}, $queueinfo->{'queue'}, $note );

    if (!$asnblock)
    {
        die "asn entry for ". $asninfo->{'asn'}. '/'. $queueinfo->{'queue'}. " failed\n";
    }

    # create asn_entry row 
    $self->_add_asn_entry_ip_entries( $asninfo->{'asn'}, $queueinfo->{'queue'} );

    $self->main->_apply_these_queues( $queueinfo->{'queue'} )
        if $self->apply;

    
}

sub
_asnremove
{
    my $self  = shift;
    my $asn   = shift;
    my $queue = shift;

    # verify asn

    # create internal queue if not exists

    # create asn_entry entry

    # 
    _unblockasnqueue

    
}


sub
asnentry
{
    my $self = shift;

    # we require an asn and a queue name
    my ($asninfo,$queue);

    # verify asn
    #
    $asninfo = $self->_fetch_asn( $self->asn );
    if (!$asninfo)
    {
        die "No asn ". $self->asn. " found\n";
    }

    $queue = $self->fetch_queue( $self->queue );
    if (!$queue)
    {
        die "No queue $queue found\n";
    }

    return $self->remove
        ? $self->_asnadd( $asninfo, $queue )
        : $self->_asnremove( $asninfo, $queue );
}


#################################################################
#################################################################
##
##


1;

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
